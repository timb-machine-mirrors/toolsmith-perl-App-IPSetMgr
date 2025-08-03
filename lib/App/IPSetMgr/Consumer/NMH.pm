#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## nmh version of Consumer
##
##
## nmh is a generic user-space lookup mechanism
## See https://code.quatermass.co.uk/jgh/nmh
##
## there is a single output namespace for each of our sets
## Bulk load is a flush and load op.
## live mode is just an add
##

package App::IPSetMgr::Consumer::NMH;

$App::IPSetMgr::Consumer::NMH::VERSION = '1.0';

use App::IPSetMgr::Consumer::base;
use base qw(App::IPSetMgr::Consumer::base);

use IO::File;
use IO::Socket;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( {}, @_, {},
        {

        'type'          => 'nmh',
        'debug'         => 0,

        '_fh'           => undef,

        'sockname'      => '@nmhd',
        'localname'     => undef,

        'table'         => undef,

        }
        );

    # we may already have v4/v6 setnames from db params
    # but set defaults if not present
    $self->table( $self->setname )
        if ! $self->table;

    $self->print( "new Consumer::NMH ", $self->Dump )
        if $self->debug;
    return $self;
}

sub
_new_handle
{
    my $self = shift;
    my $bulk = shift;

    # bulk doesn't really matter for nmh
    #
    my ($peer,$local,$sock,$lbase);

    $lbase = "ipsetmgr.nmhd.". $self->setname. '.'. $$;

    # Abstract sockets are represented in system calls
    # with a leading \0 which is somewhat tricky in 
    # a command line param (or db sourced param)
    # we adopt the same convention as nmhd and use a
    # leading @ to indicate abstract
    if ( substr( $self->sockname, 0, 1 ) eq '@' )
    {
        $peer = "\0". substr( $self->sockname, 1 );
        # and forcibly set our side as an abstract too
        $local =  "\0$lbase";
    }
    else
    {
        $peer = $self->sockname;
        $local = $self->localname || '/tmp/'. $lbase;

        # socket new gets annoyed if socket exists
        unlink $local
            if -e $local;
    }

    if ($self->dummy)
    {
        $self->print( "NMH::_new_handle: from $local to $peer\n" );
        return 0;
    }

    my $sock = IO::Socket->new(
        Domain => IO::Socket::AF_UNIX,
        Type => SOCK_DGRAM,
        Local => $local,
        Peer => $peer,
        );
    $self->fail( "Cannot create socket - $! $IO::Socket::errstr" )
        if ! $sock;

    $self->print( "_new_handle: $sock" )
	if $self->verbose;

    return $sock;
}

sub
_fhprint
{
    my $self = shift;

    my ($buffer,$length,$lbuf,$rv);

    if ($self->dummy)
    {
        ## TODO: Decide how to show dummy to nmhd
    }
    else
    {
        foreach my $line( @_ )
        {
            $self->print( $line )
                if $self->verbose;

            $buffer = "";
            $length = 64;
            foreach my $cmd( @_ )
            {
                $rv = $self->_fh->send( $cmd );
                $buffer = "";
                $length = 64;
                $rv = $self->_fh->recv($buffer, $length);
                $lbuf = length($buffer);

                $self->print( "recv:  <$rv>  $lbuf <$buffer> <$length>" );
            }
        }
    }
    return 1;
}

sub
_set_flush
{
    my $self = shift;
    my $table = shift;
    $self->_fhprint( sprintf( "%s\0Z", $table ) );
}

sub
_start
{
    my $self = shift;

    return $self->_fh
        if $self->_fh;

    $self->_fh( $self->_new_handle( @_ ) );

    return $self->_fh;
}

sub
_apply_to_table
{
    my $self = shift;
    my $table = shift;

    my ($v,$l,$ip,$pfx);

    $v = $self->verbose && ! $self->dummy;
    $pfx = $table. "\0+";

    foreach $ip( @{$_[0]} )
    {
        $ip = $ip->{'ip_orig'}
            if ref($ip);
        $l = $pfx. $ip;
        $self->print( $l )
            if $v;
        $self->_fhprint( $l )
            || $self->fail( "Failed to output $l - $!" );
    }
    return 1;
}

sub
_finish_core
{
    my $self = shift;
    if ($self->dummy)
    {
        $self->print( "_finish_core:\n" );
    }
    else
    {
        if ( $self->_fh )
        {
            $self->_fh->close;
            $self->_fh( undef );
        }
    }
    return;
}



#################################################################
#################################################################
##

sub
prepare_load
{
    my $self = shift;
    my $counts = shift;

    my ($m4,$m6);

    $self->current_sizes( $counts )
        if $counts;

    # Create a control handle
    $self->_start( 1 );

    $self->_set_flush( $self->table );

}

sub
load_entries
{
    my $self = shift;
    my $family = shift;
    my $rows = shift;

    # perform bulk load of rows.
    # family should be '4' or '6'
    $self->_apply_to_table( $self->table, $rows );
}

sub
complete_load
{
    my $self = shift;

    # and close the stream handle.
    $self->_finish_core;

}

sub
reload
{
    my $self = shift;

    my $post = shift || 0;

    # close any open fh in %pre
    $self->_finish_core
        if ! $post && $self->_fh;

    return;
}

sub
live_mode
{
    my $self = shift;
    my $enable = shift;

    $self->SUPER::live_mode( $enable);

    # prepare for live data
    # Reset to non-temp names

    # close any existing handle
    $self->_finish_core;
    if ($enable)
    {
        $self->_start( 0 );
    }
    return;
}

sub
live_entry
{
    my $self = shift;

    # Create a live control handle
    $self->_start( 0 )
        if ! $self->_fh;

    $self->_apply_to_table( $self->table, @_ );

}


1;


#################################################################
#################################################################

__END__

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################

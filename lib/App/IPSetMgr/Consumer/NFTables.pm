#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## NFTables version of Consumer
##
##
## nftables takes a slightly different approach, there being
## no swap or rename operations. Instead one has to operate
## via the file (-f xxxx or -f -) mechanism which provides
## for atomic operations. This also allow sufficient protection
## for the shell-meta needed in the data formats
##
## For a bulk load we have to use a single handle for the
## duration of each family and perform all ops on that handle.
##
## For a live mode it looks like we can use the "interactive"
## option and discard output.
##
 
package App::IPSetMgr::Consumer::NFTables;

$App::IPSetMgr::Consumer::NFTables::VERSION = '1.2';

use App::IPSetMgr::Consumer::base;
use base qw(App::IPSetMgr::Consumer::base);

use IO::File;

#use Data::Dumper;
#$Data::Dumper::Indent = 1;
#$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( {}, @_, {},
        {

        'type'          => 'ipset',
        'debug'         => 0,

        'maxsize'       => 65536,
        'expansion'     => 65536,
        'explicit_max'  => 0,

        '_fh'           => undef,


        # table name, plausible default
        'table_name'    => 'global',

        # ipset names
        'setname_v4'    => undef,
        'setname_v6'    => undef,

        }
        );

    # we may already have v4/v6 setnames from db params
    # but set defaults if not present
    $self->setname_v4( $self->setname. '_4' )
        if ! $self->setname_v4;
    $self->setname_v6( $self->setname. '_6' )
        if ! $self->setname_v6;

    $self->print( "new Consumer::NFTables ", $self->Dump )
        if $self->debug;
    return $self;
}

sub
_new_handle
{
    my $self = shift;
    my $bulk = shift;

    my $fname = $bulk ? '| nft -f -' : '| nft -i';

    $fname .= ' >/dev/null 2>/dev/null'
        if ! $self->debug;

    $self->print( "_new_handle: $fname" )
	if $self->verbose;

    return new IO::File( $fname ) || $self->fail( "failed to open nft handle = $!" );
}

sub
_fhprint
{
    my $self = shift;

    if ($self->dummy)
    {
        foreach my $line( @_ )
        {
            $self->print( $line );
        }
    }
    else
    {
        foreach my $line( @_ )
        {
            $self->print( $line )
                if $self->verbose;
            $self->_fh->print( $line. "\n" );
        }
    }
}

sub
_set_create
{
    my $self = shift;
    my $setname = shift;
    my $family = shift;
    my $maxelem = shift;

    my $tablename = $self->table_name;
    my $iptype = $family eq '4' ? 'ipv4_addr' : 'ipv6_addr';

    # Standard method
    $self->fail("Handle not open for set_create")
        if ! $self->_fh;

    $self->_fhprint( "add table inet $tablename" );
    $self->_fhprint( "destroy set inet $tablename $setname" );
    $self->_fhprint( "add set inet $tablename $setname { type $iptype; size $maxelem; auto-merge; flags interval; }" );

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
_apply_to_set
{
    my $self = shift;
    my $setname = shift;

    my ($v,$l,$ip,$pfx);

    $v = $self->verbose && ! $self->dummy;
    $pfx = 'add element inet '. $self->table_name. ' '. $setname. ' { ';

    foreach $ip( @{$_[0]} )
    {
        $ip = $ip->{'ip_orig'}
            if ref($ip);
        $l = $pfx. $ip. ' }';
        $self->print( $l )
            if $v;
        $self->_fhprint( $l. "\n" )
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

    # create sets
    $self->_set_create( $self->setname_v4, '4', $m4 = $self->calculate_set_size( $self->_count_4 ) );
    $self->_set_create( $self->setname_v6, '6', $m6 = $self->calculate_set_size( $self->_count_6 ) );

    $self->maximum_sizes( { '4' => $m4, '6' => $m6 } );
}

sub
load_entries
{
    my $self = shift;
    my $family = shift;
    my $rows = shift;

    # perform bulk load of rows.
    # family should be '4' or '6'
    $self->_apply_to_set( ($family eq '4' ) ? $self->setname_v4 : $self->setname_v6, $rows );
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

    $self->_apply_to_set( @_ );

    ## TODO: need to either count how many, return how many
    ## and/or run a min-left variable to know when to reload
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

#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## IPSet version of Apply

package App::IPBlockMgr::Apply::IPSet;

use App::IPBlockMgr::Apply;
use base qw(App::IPBlockMgr::Apply);

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( {}, @_,
        {
        'type'          => 'ipset',
        'family'        => '4',
        'debug'         => 1,

        'maxsize'       => 65536,
        'expansion'     => 65536,

        'outq'          => undef,
        '_fh'           => undef,
	'_finish'	=> undef,
        }
        );

    return $self;
}

sub
_out
{
    my $self = shift;
    my $line = shift;
    print STDERR "$line\n"
        if $self->debug;
    $self->_fh->print( $line. "\n" );
}

sub
_q_flush
{
    my $self = shift;
    foreach(@_)
    {
        $self->_out( "flush $_ -exist -quiet" );
    }
}

sub
_q_destroy
{
    my $self = shift;
    foreach(@_)
    {
        $self->_out( "destroy $_ -exist -quiet" );
    }
}


sub
_q_create
{
    my $self = shift;
    my $qname = shift;

    my ($e,$m,$maxelem,$mod,$halfmod);

    $mod     = 65536;
    $halfmod = 32768;

    # How much room to allow for expansion
    # 
    $e = $self->expansion;
    $e = $mod
        if $e < $mod;
    # and make it modulo $mod;
    $e = int($e / $mod) * $mod;

    if ( $self->maxsize < $halfmod )
    {
        $maxelem = $mod;
    }
    else
    {
        $maxelem = ( (int($self->maxsize / $mod) + 1 ) * $mod ) + $e;
    }

    $self->_out( join( ' ',
        'create ',
        $qname,
        'hash:net family',
        ($self->family eq '4') ? 'inet':'inet6',
        'maxelem',
        $maxelem,
        '-exist -quiet' ) );
}

sub
_q_swap
{
    my $self = shift;
    my $q1 = shift;
    my $q2 = shift;
    $self->_out( join( ' ', 'swap', $q1, $q2 ) );
}

sub
start
{
    my $self = shift;

    return $self->_fh
        if $self->_fh;

    # We make the distinction between a bulk operation and
    # a single (or limited set) op because the restore option
    # commits when the queue context changes so large operations
    # take effect after all the loading completes and allow for
    # less interference with intended q use.
    # with the '-' version a given input line is acted on immediately
    # which is preferred when streaming entries and allows the handle
    # to be kept open, rather than forcing context changes on the stream
    # or running a sub-command for every entry.
    my $bulk = shift;
    my $cmd = $bulk ? '|ipset restore >/dev/null' : '|ipset - >/dev/null';

    my $fh = $self->_fh( new IO::File( $cmd ) );

    return $self->_fh;
}

sub
start_new_set
{
    my $self = shift;

    # start the file handle
    $self->start( 1 );

    # Arrange for pre-finish callback
    $self->_finish( \&finish_new_set );

    # Time to start the queue.
    $self->outq( $self->name. '_new_'. $$ );

    # Ensure the eventual target exists ready for the swap
    $self->_q_create( $self->name );

    # and create the work Q with required params
    $self->_q_create( $self->outq );

    # in case it already existed, flush it.
    $self->_q_flush( $self->outq );

    return $self->_fh;
}

sub
apply
{
    my $self = shift;

    return 0
	if ! $self->outq;

    $self->start
        if ! $self->_fh;

    foreach( @_ )
    {
        $self->_out( "add ". $self->outq. " $_ -exist" );
    }
    return 1;
}

sub
_finish_core
{
    my $self = shift;
    if ( $self->_fh )
    {
        $self->_fh->close;
        $self->_fh( undef );
    }
    return;
}

sub
finish_new_set
{
    my $self = shift;

    if ($self->_fh)
    {
        # and make it live
        $self->_q_swap( $self->outq, $self->name );

        # and now we kill the non-live one.
        $self->_q_destroy( $self->outq );

        # and the file handle
        $self->_finish_core;
    }
    return;
}

sub
finish
{
    my $self = shift;

    # In case there were no db entries
    $self->start
        if ! $self->_fh;

    my $finish = $self->_finish;

    # Call any defined pre-finish
    $finish->( $self )
	if $finish;

    # and in case it didn't do the final bit
    $self->_finish_core;

    return;
}


1;


#################################################################
#################################################################

__END__

=head1 NAME

B<ipblockmgr> - manage ip blocking

=head1 SYNOPSIS

ipblockmgr [options] --command cmd [parameters]


=head1 OPTIONS

=over 8

=back

=head1 VERSION

version 2.0


=cut

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
